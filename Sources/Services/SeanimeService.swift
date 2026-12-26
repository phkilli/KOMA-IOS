import Foundation
import UIKit

enum AnimePlayerPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case koma = "Koma Player"
    case vlc = "VLC"
    case infuse = "Infuse"
    case outplayer = "Outplayer"
    case ask = "Ask Every Time"

    var id: String { rawValue }

    var isExternal: Bool {
        switch self {
        case .vlc, .infuse, .outplayer: return true
        case .koma, .ask: return false
        }
    }

    var icon: String {
        switch self {
        case .koma: return "play.rectangle.fill"
        case .vlc: return "play.circle.fill"
        case .infuse: return "film.fill"
        case .outplayer: return "play.tv.fill"
        case .ask: return "questionmark.circle.fill"
        }
    }
}

struct ExternalPlaybackPendingMark: Identifiable, Equatable {
    let id = UUID()
    let item: MediaItem
    let episodeNumber: Int
    let playerName: String
}

struct SeanimeConfig: Codable, Hashable, Sendable {
    var serverURL: String
    var authToken: String

    var normalizedBaseURL: String {
        var trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    var isConfigured: Bool {
        guard !normalizedBaseURL.isEmpty,
              let url = URL(string: normalizedBaseURL),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return false
        }
        return true
    }
}

struct SeanimeServerStatus: Codable, Hashable, Sendable {
    let version: String
    let versionName: String?
    let serverReady: Bool?
    let serverHasPassword: Bool?
}

struct SeanimeProvider: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lang: String?
    let episodeServers: [String]?
    let supportsDub: Bool?

    var supportsDubAudio: Bool {
        supportsDub ?? false
    }
}

struct SeanimeEpisode: Codable, Identifiable, Hashable, Sendable {
    var id: Int { number }
    let number: Int
    let title: String?
    let image: String?
    let description: String?
}

struct SeanimeSubtitle: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let language: String
    let isDefault: Bool?
}

struct SeanimeVideoSource: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(server ?? "")|\(quality ?? "")|\(url)" }
    let server: String?
    let url: String
    let quality: String?
    let type: String?
    let headers: [String: String]?
    let subtitles: [SeanimeSubtitle]?

    var displayLabel: String {
        let srv = (server?.isEmpty == false) ? server! : "Stream"
        let qual = (quality?.isEmpty == false) ? quality! : (type?.uppercased() ?? "auto")
        if srv.lowercased() == qual.lowercased() {
            return srv
        }
        return "\(srv) · \(qual)"
    }
}

struct SeanimeEpisodeSources: Codable, Hashable, Sendable {
    let number: Int
    let videoSources: [SeanimeVideoSource]
}

struct SeanimeResolvedPlayback: Sendable {
    let providerId: String
    let providerName: String
    let episodes: [SeanimeEpisode]
    let sources: SeanimeEpisodeSources
    let checkedProviders: [String]
}

struct SeanimeProviderMatch: Identifiable, Hashable, Sendable {
    var id: String { providerId }
    let providerId: String
    let providerName: String
    let episodeCount: Int
    let episodes: [SeanimeEpisode]
    let supportsDub: Bool
    let isDub: Bool
    var isDirectRepo: Bool = false
    var directModule: DirectSourceModule? = nil
    var directMediaId: String? = nil
    var directEpisodes: [DirectEpisode] = []
}

enum SeanimeProviderSearchEvent: Sendable {
    case progress(completed: Int, total: Int, providerName: String)
    case match(SeanimeProviderMatch)
}

enum SeanimeError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(Int)
    case emptyResponse
    case noSources
    case noDubProviders
    case noStreamFound(String, checkedCount: Int)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Seanime server URL is not configured."
        case .invalidURL:
            return "Invalid Seanime server URL."
        case .httpError(let code):
            return "Seanime server returned HTTP \(code)."
        case .emptyResponse:
            return "Seanime returned an empty response."
        case .noSources:
            return "No playable video sources found for this episode."
        case .noDubProviders:
            return "None of your installed Seanime providers support English Dub."
        case .noStreamFound(let detail, _):
            return detail
        }
    }
}

private struct SeanimeEpisodeCacheKey: Hashable, Sendable {
    let anilistId: Int
    let provider: String
    let dub: Bool
}

private struct SeanimeSourceCacheKey: Hashable, Sendable {
    let anilistId: Int
    let episodeNumber: Int
    let provider: String
    let dub: Bool
}

private actor SeanimeResponseCache {
    private struct TimedEntry<Value: Sendable>: Sendable {
        let value: Value
        let storedAt: Date
    }

    private var episodesCache: [SeanimeEpisodeCacheKey: TimedEntry<[SeanimeEpisode]>] = [:]
    private var sourcesCache: [SeanimeSourceCacheKey: TimedEntry<SeanimeEpisodeSources>] = [:]
    private let episodeTTL: TimeInterval = 300
    private let sourceTTL: TimeInterval = 120

    func episodes(for key: SeanimeEpisodeCacheKey) -> [SeanimeEpisode]? {
        guard let entry = episodesCache[key] else { return nil }
        if Date().timeIntervalSince(entry.storedAt) > episodeTTL {
            episodesCache.removeValue(forKey: key)
            return nil
        }
        return entry.value
    }

    func storeEpisodes(_ episodes: [SeanimeEpisode], for key: SeanimeEpisodeCacheKey) {
        episodesCache[key] = TimedEntry(value: episodes, storedAt: Date())
    }

    func sources(for key: SeanimeSourceCacheKey) -> SeanimeEpisodeSources? {
        guard let entry = sourcesCache[key] else { return nil }
        if Date().timeIntervalSince(entry.storedAt) > sourceTTL {
            sourcesCache.removeValue(forKey: key)
            return nil
        }
        return entry.value
    }

    func storeSources(_ sources: SeanimeEpisodeSources, for key: SeanimeSourceCacheKey) {
        sourcesCache[key] = TimedEntry(value: sources, storedAt: Date())
    }

    func invalidate(anilistId: Int) {
        episodesCache = episodesCache.filter { $0.key.anilistId != anilistId }
        sourcesCache = sourcesCache.filter { $0.key.anilistId != anilistId }
    }
}

final class SeanimeService: Sendable {
    private let responseCache = SeanimeResponseCache()

    func invalidateCache(for anilistId: Int) async {
        await responseCache.invalidate(anilistId: anilistId)
    }
    private func makeRequest(
        config: SeanimeConfig,
        path: String,
        method: String = "GET",
        body: [String: Any]? = nil,
        timeout: TimeInterval = 20
    ) throws -> URLRequest {
        guard config.isConfigured else { throw SeanimeError.notConfigured }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: config.normalizedBaseURL + cleanPath) else {
            throw SeanimeError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = config.authToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        return request
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SeanimeError.emptyResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw SeanimeError.httpError(http.statusCode)
        }
        guard !data.isEmpty else {
            throw SeanimeError.emptyResponse
        }
        return data
    }

    func testConnection(config: SeanimeConfig) async throws -> SeanimeServerStatus {
        let req = try makeRequest(config: config, path: "/api/v1/status", method: "GET", timeout: 10)
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeServerStatus>.self, from: data)
        return decoded.data
    }

    func fetchProviders(config: SeanimeConfig) async throws -> [SeanimeProvider] {
        let req = try makeRequest(
            config: config,
            path: "/api/v1/extensions/list/onlinestream-provider",
            method: "GET",
            timeout: 15
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<[SeanimeProvider]>.self, from: data)
        return decoded.data
    }

    func fetchEpisodes(
        config: SeanimeConfig,
        anilistId: Int,
        provider: String,
        dub: Bool,
        timeout: TimeInterval = 14,
        bypassCache: Bool = false
    ) async throws -> [SeanimeEpisode] {
        let cacheKey = SeanimeEpisodeCacheKey(anilistId: anilistId, provider: provider, dub: dub)
        if !bypassCache, let cached = await responseCache.episodes(for: cacheKey) {
            return cached
        }

        // Seanime v3.10.5 Go backend reads "dubbed" (bool) in episode-list & episode-source
        let body: [String: Any] = [
            "mediaId": anilistId,
            "provider": provider,
            "dubbed": dub
        ]
        let req = try makeRequest(
            config: config,
            path: "/api/v1/onlinestream/episode-list",
            method: "POST",
            body: body,
            timeout: timeout
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeEpisodeListPayload>.self, from: data)
        let sorted = (decoded.data.episodes ?? []).sorted { $0.number < $1.number }
        if !sorted.isEmpty {
            await responseCache.storeEpisodes(sorted, for: cacheKey)
        }
        return sorted
    }

    func fetchEpisodeSources(
        config: SeanimeConfig,
        anilistId: Int,
        episodeNumber: Int,
        provider: String,
        dub: Bool,
        timeout: TimeInterval = 16,
        bypassCache: Bool = false
    ) async throws -> SeanimeEpisodeSources {
        let cacheKey = SeanimeSourceCacheKey(
            anilistId: anilistId,
            episodeNumber: episodeNumber,
            provider: provider,
            dub: dub
        )
        if !bypassCache, let cached = await responseCache.sources(for: cacheKey) {
            return cached
        }

        let body: [String: Any] = [
            "mediaId": anilistId,
            "episodeNumber": episodeNumber,
            "provider": provider,
            "dubbed": dub
        ]
        let req = try makeRequest(
            config: config,
            path: "/api/v1/onlinestream/episode-source",
            method: "POST",
            body: body,
            timeout: timeout
        )
        let data = try await perform(req)
        let decoded = try JSONDecoder().decode(SeanimeEnvelope<SeanimeEpisodeSources>.self, from: data)
        if decoded.data.videoSources.isEmpty {
            throw SeanimeError.noSources
        }
        await responseCache.storeSources(decoded.data, for: cacheKey)
        return decoded.data
    }

    static func isAdultProvider(_ prov: SeanimeProvider) -> Bool {
        let lowerId = prov.id.lowercased()
        let lowerName = prov.name.lowercased()
        return lowerId.contains("18")
            || lowerName.contains("18+")
            || lowerId.contains("hentai")
            || lowerName.contains("hentai")
            || lowerId.contains("nsfw")
            || lowerId.contains("hanime")
            || lowerName.contains("hanime")
    }

    // MARK: - Provider Ordering & Dub/Sub Fallback
    func orderedProviders(
        from providers: [SeanimeProvider],
        preferredId: String,
        dub: Bool,
        includeNsfw: Bool = false,
        priorityProviderIds: [String] = [],
        excludedProviderIds: Set<String> = []
    ) -> [SeanimeProvider] {
        let eligible = providers.filter { prov in
            if !includeNsfw && Self.isAdultProvider(prov) { return false }
            if excludedProviderIds.contains(prov.id) { return false }
            return dub ? prov.supportsDubAudio : true
        }

        let defaultPriorityOrder = [
            "aq-anizone",
            "aq-anikoto",
            "animeheaven",
            "animex-online-streaming",
            "miruro-v2",
            "kaa",
            "anineko",
            "animeya",
            "hianime",
            "animo"
        ]
        let userPriority = Dictionary(uniqueKeysWithValues: priorityProviderIds.enumerated().map { ($1, $0) })

        return eligible.sorted { a, b in
            if a.id == preferredId && b.id != preferredId { return true }
            if b.id == preferredId && a.id != preferredId { return false }

            let userA = userPriority[a.id] ?? Int.max
            let userB = userPriority[b.id] ?? Int.max
            if userA != userB { return userA < userB }

            let idxA = defaultPriorityOrder.firstIndex(of: a.id) ?? Int.max
            let idxB = defaultPriorityOrder.firstIndex(of: b.id) ?? Int.max
            if idxA != idxB { return idxA < idxB }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func searchProvidersStreaming(
        config: SeanimeConfig,
        anilistId: Int,
        providers: [SeanimeProvider],
        preferDub: Bool,
        includeNsfw: Bool = false,
        priorityProviderIds: [String] = [],
        excludedProviderIds: Set<String> = []
    ) -> AsyncStream<SeanimeProviderSearchEvent> {
        let ordered = orderedProviders(
            from: providers,
            preferredId: "",
            dub: preferDub,
            includeNsfw: includeNsfw,
            priorityProviderIds: priorityProviderIds,
            excludedProviderIds: excludedProviderIds
        )
        return AsyncStream { continuation in
            let task = Task {
                guard config.isConfigured, !ordered.isEmpty else {
                    continuation.finish()
                    return
                }
                let total = ordered.count
                let maxConcurrent = 3
                var completed = 0

                await withTaskGroup(of: (SeanimeProvider, [SeanimeEpisode]?).self) { group in
                    var iterator = ordered.makeIterator()

                    func enqueueNext() {
                        guard !Task.isCancelled, let prov = iterator.next() else { return }
                        group.addTask {
                            let eps = try? await self.fetchEpisodes(
                                config: config,
                                anilistId: anilistId,
                                provider: prov.id,
                                dub: preferDub,
                                timeout: 7
                            )
                            return (prov, eps)
                        }
                    }

                    for _ in 0..<min(maxConcurrent, total) {
                        enqueueNext()
                    }

                    for await (prov, eps) in group {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        completed += 1
                        if let eps, !eps.isEmpty {
                            continuation.yield(
                                .match(
                                    SeanimeProviderMatch(
                                        providerId: prov.id,
                                        providerName: prov.name,
                                        episodeCount: eps.count,
                                        episodes: eps,
                                        supportsDub: prov.supportsDubAudio,
                                        isDub: preferDub
                                    )
                                )
                            )
                        }
                        continuation.yield(.progress(completed: completed, total: total, providerName: prov.name))
                        enqueueNext()
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    func fetchEpisodesWithFallback(
        config: SeanimeConfig,
        anilistId: Int,
        preferredProvider: String,
        allProviders: [SeanimeProvider],
        dub: Bool,
        includeNsfw: Bool = false,
        priorityProviderIds: [String] = [],
        excludedProviderIds: Set<String> = []
    ) async throws -> (providerId: String, providerName: String, episodes: [SeanimeEpisode], checked: [String]) {
        let candidates = orderedProviders(
            from: allProviders,
            preferredId: preferredProvider,
            dub: dub,
            includeNsfw: includeNsfw,
            priorityProviderIds: priorityProviderIds,
            excludedProviderIds: excludedProviderIds
        )
        let fallbackList: [SeanimeProvider]
        if candidates.isEmpty {
            if dub {
                throw SeanimeError.noDubProviders
            }
            fallbackList = preferredProvider.isEmpty ? [] : [
                SeanimeProvider(id: preferredProvider, name: preferredProvider, lang: nil, episodeServers: nil, supportsDub: dub)
            ]
        } else {
            fallbackList = Array(candidates.prefix(12))
        }

        var checkedNames: [String] = []
        for prov in fallbackList {
            try Task.checkCancellation()
            checkedNames.append(prov.name)
            if let eps = try? await fetchEpisodes(
                config: config,
                anilistId: anilistId,
                provider: prov.id,
                dub: dub,
                timeout: 12
            ), !eps.isEmpty {
                return (prov.id, prov.name, eps, checkedNames)
            }
        }

        let audioLabel = dub ? "English Dub" : "Sub"
        let checkedText = checkedNames.isEmpty ? "none" : checkedNames.joined(separator: ", ")
        throw SeanimeError.noStreamFound(
            "No \(audioLabel) episodes found across \(checkedNames.count) provider\(checkedNames.count == 1 ? "" : "s") (\(checkedText)).",
            checkedCount: checkedNames.count
        )
    }

    func fetchSourcesWithFallback(
        config: SeanimeConfig,
        anilistId: Int,
        episodeNumber: Int,
        preferredProvider: String,
        allProviders: [SeanimeProvider],
        dub: Bool,
        includeNsfw: Bool = false,
        priorityProviderIds: [String] = [],
        excludedProviderIds: Set<String> = []
    ) async throws -> SeanimeResolvedPlayback {
        let candidates = orderedProviders(
            from: allProviders,
            preferredId: preferredProvider,
            dub: dub,
            includeNsfw: includeNsfw,
            priorityProviderIds: priorityProviderIds,
            excludedProviderIds: excludedProviderIds
        )
        let fallbackList: [SeanimeProvider]
        if candidates.isEmpty {
            if dub {
                throw SeanimeError.noDubProviders
            }
            fallbackList = preferredProvider.isEmpty ? [] : [
                SeanimeProvider(id: preferredProvider, name: preferredProvider, lang: nil, episodeServers: nil, supportsDub: dub)
            ]
        } else {
            fallbackList = Array(candidates.prefix(12))
        }

        var checkedNames: [String] = []
        for prov in fallbackList {
            try Task.checkCancellation()
            checkedNames.append(prov.name)

            // Always fetch the episode list for this exact (mediaId, provider, dub) before requesting sources
            guard let eps = try? await fetchEpisodes(
                config: config,
                anilistId: anilistId,
                provider: prov.id,
                dub: dub,
                timeout: 12
            ), !eps.isEmpty else {
                continue
            }

            let targetEp = eps.contains(where: { $0.number == episodeNumber })
                ? episodeNumber
                : (eps.first?.number ?? episodeNumber)

            if let srcs = try? await fetchEpisodeSources(
                config: config,
                anilistId: anilistId,
                episodeNumber: targetEp,
                provider: prov.id,
                dub: dub,
                timeout: 15
            ) {
                let filtered = filterSources(srcs.videoSources, forDub: dub)
                if !filtered.isEmpty {
                    let cleanSources = SeanimeEpisodeSources(number: srcs.number, videoSources: filtered)
                    return SeanimeResolvedPlayback(
                        providerId: prov.id,
                        providerName: prov.name,
                        episodes: eps,
                        sources: cleanSources,
                        checkedProviders: checkedNames
                    )
                }
            }
        }

        let audioLabel = dub ? "English Dub" : "Sub"
        let checkedText = checkedNames.isEmpty ? "none" : checkedNames.joined(separator: ", ")
        throw SeanimeError.noStreamFound(
            "No \(audioLabel) streams found for Ep. \(episodeNumber) across \(checkedNames.count) provider\(checkedNames.count == 1 ? "" : "s") (\(checkedText)).",
            checkedCount: checkedNames.count
        )
    }

    func filterSources(_ sources: [SeanimeVideoSource], forDub dub: Bool) -> [SeanimeVideoSource] {
        let matching = sources.filter { src in
            let meta = "\(src.server ?? "") \(src.quality ?? "")".lowercased()
            let tagsDub = meta.contains("dub")
            let tagsSub = meta.contains("sub")
            if dub {
                // Exclude sources explicitly tagged Sub-only when Dub is requested
                return !(tagsSub && !tagsDub)
            } else {
                // Exclude sources explicitly tagged Dub-only when Sub is requested
                return !(tagsDub && !tagsSub)
            }
        }
        return matching
    }

    func preferredVideoSource(from sources: [SeanimeVideoSource], dub: Bool) -> SeanimeVideoSource? {
        let candidates = filterSources(sources, forDub: dub)
        let pool = candidates.isEmpty ? sources : candidates
        if dub {
            if let dubMatch = pool.first(where: {
                let s = ($0.server ?? "").lowercased()
                let q = ($0.quality ?? "").lowercased()
                return (s.contains("dub") || q.contains("dub")) && ($0.type ?? "").lowercased() == "m3u8"
            }) ?? pool.first(where: {
                let s = ($0.server ?? "").lowercased()
                let q = ($0.quality ?? "").lowercased()
                return s.contains("dub") || q.contains("dub")
            }) {
                return dubMatch
            }
        } else {
            if let subMatch = pool.first(where: {
                let s = ($0.server ?? "").lowercased()
                let q = ($0.quality ?? "").lowercased()
                return (s.contains("sub") || q.contains("sub")) && ($0.type ?? "").lowercased() == "m3u8"
            }) ?? pool.first(where: {
                let s = ($0.server ?? "").lowercased()
                let q = ($0.quality ?? "").lowercased()
                return s.contains("sub") || q.contains("sub")
            }) {
                return subMatch
            }
        }
        return pool.first(where: { ($0.type ?? "").lowercased() == "m3u8" }) ?? pool.first
    }

    func proxiedStreamURL(config: SeanimeConfig, source: SeanimeVideoSource) -> (url: URL, usedProxy: Bool)? {
        guard let directURL = URL(string: source.url) else { return nil }
        guard let headers = source.headers, !headers.isEmpty, config.isConfigured,
              let headerData = try? JSONSerialization.data(withJSONObject: headers),
              let headerJSON = String(data: headerData, encoding: .utf8),
              var components = URLComponents(string: config.normalizedBaseURL + "/api/v1/proxy") else {
            return (directURL, false)
        }
        components.queryItems = [
            URLQueryItem(name: "url", value: source.url),
            URLQueryItem(name: "headers", value: headerJSON)
        ]
        if let proxyURL = components.url {
            return (proxyURL, true)
        }
        return (directURL, false)
    }
}

// MARK: - External iOS Video Player Launcher (VLC, Infuse, Outplayer)
enum ExternalPlayerLauncher {
    private static let strictQueryValueAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func encodeQueryValue(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: strictQueryValueAllowed) ?? raw
    }

    @MainActor
    static func copyStreamURL(_ url: URL) {
        UIPasteboard.general.string = url.absoluteString
    }

    @MainActor
    static func isInstalled(_ player: AnimePlayerPreference) -> Bool {
        let scheme: String
        switch player {
        case .vlc: scheme = "vlc-x-callback://"
        case .infuse: scheme = "infuse://"
        case .outplayer: scheme = "outplayer://"
        case .koma, .ask: return true
        }
        guard let url = URL(string: scheme) else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    @MainActor
    static func open(
        player: AnimePlayerPreference,
        streamURL: URL,
        subtitleURL: URL?,
        isDub: Bool
    ) -> Bool {
        let encodedStream = encodeQueryValue(streamURL.absoluteString)

        switch player {
        case .vlc:
            var callbackStr = "vlc-x-callback://x-callback-url/stream?url=\(encodedStream)"
            if !isDub, let sub = subtitleURL {
                let encodedSub = encodeQueryValue(sub.absoluteString)
                callbackStr += "&sub=\(encodedSub)"
            }
            if let callbackURL = URL(string: callbackStr), UIApplication.shared.canOpenURL(callbackURL) {
                UIApplication.shared.open(callbackURL)
                return true
            }
            if let fallbackURL = URL(string: "vlc://\(streamURL.absoluteString)"),
               UIApplication.shared.canOpenURL(fallbackURL) {
                UIApplication.shared.open(fallbackURL)
                return true
            }
            return false

        case .infuse:
            guard let url = URL(string: "infuse://x-callback-url/play?url=\(encodedStream)"),
                  UIApplication.shared.canOpenURL(url) else {
                return false
            }
            UIApplication.shared.open(url)
            return true

        case .outplayer:
            guard let url = URL(string: "outplayer://\(streamURL.absoluteString)"),
                  UIApplication.shared.canOpenURL(url) else {
                return false
            }
            UIApplication.shared.open(url)
            return true

        case .koma, .ask:
            return false
        }
    }
}

// MARK: - AniSkip API (Opening / Ending Skip Timestamps)
struct AniSkipInterval: Hashable, Sendable, Identifiable {
    var id: String { "\(skipType)-\(startTime)-\(endTime)" }
    let skipType: String
    let startTime: Double
    let endTime: Double

    var label: String {
        switch skipType.lowercased() {
        case "op", "mixed-op": return "Skip Intro"
        case "ed", "mixed-ed": return "Skip Outro"
        case "recap": return "Skip Recap"
        default: return "Skip"
        }
    }
}

enum AniSkipService {
    static func fetchSkipTimes(malId: Int, episodeNumber: Int) async -> [AniSkipInterval] {
        guard malId > 0, episodeNumber > 0,
              let url = URL(string: "https://api.aniskip.com/v2/skip-times/\(malId)/\(episodeNumber)?types=op&types=ed&episodeLength=0") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(AniSkipResponse.self, from: data),
              decoded.found == true else {
            return []
        }

        return (decoded.results ?? []).compactMap { item in
            guard let interval = item.interval,
                  interval.endTime > interval.startTime else { return nil }
            return AniSkipInterval(
                skipType: item.skipType ?? "op",
                startTime: interval.startTime,
                endTime: interval.endTime
            )
        }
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

// MARK: - AniZip Rich Episode Metadata (16:9 Stills, Titles, Runtime, Summaries)
struct RichEpisodeMetadata: Hashable, Sendable {
    let number: Int
    let title: String?
    let summary: String?
    let thumbnailURL: String?
    let airDate: String?
    let runtimeMinutes: Int?
}

actor EpisodeMetadataService {
    static let shared = EpisodeMetadataService()
    private var cache: [Int: [Int: RichEpisodeMetadata]] = [:]

    func fetchMetadata(anilistId: Int) async -> [Int: RichEpisodeMetadata] {
        if let cached = cache[anilistId] {
            return cached
        }
        guard let url = URL(string: "https://api.ani.zip/mappings?anilist_id=\(anilistId)") else {
            return [:]
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(AniZipMappingResponse.self, from: data),
              let episodesMap = decoded.episodes else {
            return [:]
        }

        var result: [Int: RichEpisodeMetadata] = [:]
        for (key, ep) in episodesMap {
            let num = ep.episodeNumber ?? Int(key)
            guard let num, num > 0 else { continue }
            let title = ep.title?.en ?? ep.title?.xJat ?? ep.title?.ja
            let meta = RichEpisodeMetadata(
                number: num,
                title: title,
                summary: ep.overview ?? ep.summary,
                thumbnailURL: ep.image,
                airDate: ep.airDate,
                runtimeMinutes: ep.length
            )
            result[num] = meta
        }

        cache[anilistId] = result
        return result
    }
}

private struct AniZipMappingResponse: Decodable {
    let episodes: [String: AniZipEpisodeDTO]?
}

private struct AniZipEpisodeDTO: Decodable {
    let episodeNumber: Int?
    let title: AniZipTitleDTO?
    let overview: String?
    let summary: String?
    let image: String?
    let airDate: String?
    let length: Int?
}

private struct AniZipTitleDTO: Decodable {
    let en: String?
    let ja: String?
    let xJat: String?

    enum CodingKeys: String, CodingKey {
        case en
        case ja
        case xJat = "x-jat"
    }
}

private struct SeanimeEnvelope<T: Decodable>: Decodable {
    let data: T
}

private struct SeanimeEpisodeListPayload: Decodable {
    let episodes: [SeanimeEpisode]?
}
