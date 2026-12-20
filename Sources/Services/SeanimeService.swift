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

enum SeanimeError: LocalizedError {
    case notConfigured
    case invalidURL
    case httpError(Int)
    case emptyResponse
    case noSources
    case noDubProviders
    case noStreamFound(String)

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
        case .noStreamFound(let detail):
            return detail
        }
    }
}

final class SeanimeService: Sendable {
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
        timeout: TimeInterval = 14
    ) async throws -> [SeanimeEpisode] {
        let body: [String: Any] = [
            "mediaId": anilistId,
            "provider": provider,
            "dub": dub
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
        return (decoded.data.episodes ?? []).sorted { $0.number < $1.number }
    }

    func fetchEpisodeSources(
        config: SeanimeConfig,
        anilistId: Int,
        episodeNumber: Int,
        provider: String,
        dub: Bool,
        timeout: TimeInterval = 16
    ) async throws -> SeanimeEpisodeSources {
        let body: [String: Any] = [
            "mediaId": anilistId,
            "episodeNumber": episodeNumber,
            "provider": provider,
            "dub": dub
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
        return decoded.data
    }

    // MARK: - Provider Ordering & Dub/Sub Fallback
    func orderedProviders(
        from providers: [SeanimeProvider],
        preferredId: String,
        dub: Bool
    ) -> [SeanimeProvider] {
        let eligible = providers.filter { prov in
            let isAdult = prov.id.contains("18") || prov.name.contains("18+") || prov.id.contains("hentai")
            if isAdult { return false }
            return dub ? prov.supportsDubAudio : true
        }

        let priorityOrder = [
            "aq-anizone",
            "aq-anikoto",
            "kaa",
            "miruro-v2",
            "animeheaven",
            "anineko",
            "animeya",
            "hianime",
            "animo"
        ]

        return eligible.sorted { a, b in
            if a.id == preferredId && b.id != preferredId { return true }
            if b.id == preferredId && a.id != preferredId { return false }

            let idxA = priorityOrder.firstIndex(of: a.id) ?? Int.max
            let idxB = priorityOrder.firstIndex(of: b.id) ?? Int.max
            if idxA != idxB { return idxA < idxB }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func fetchEpisodesWithFallback(
        config: SeanimeConfig,
        anilistId: Int,
        preferredProvider: String,
        allProviders: [SeanimeProvider],
        dub: Bool
    ) async throws -> (providerId: String, episodes: [SeanimeEpisode], checked: [String]) {
        let candidates = orderedProviders(from: allProviders, preferredId: preferredProvider, dub: dub)
        let fallbackList: [SeanimeProvider]
        if candidates.isEmpty {
            if dub {
                throw SeanimeError.noDubProviders
            }
            fallbackList = preferredProvider.isEmpty ? [] : [
                SeanimeProvider(id: preferredProvider, name: preferredProvider, lang: nil, episodeServers: nil, supportsDub: dub)
            ]
        } else {
            fallbackList = Array(candidates.prefix(6))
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
                return (prov.id, eps, checkedNames)
            }
        }

        let audioLabel = dub ? "English Dub" : "Sub"
        let checkedText = checkedNames.isEmpty ? "none" : checkedNames.joined(separator: ", ")
        throw SeanimeError.noStreamFound("No \(audioLabel) episodes found (checked: \(checkedText)).")
    }

    func fetchSourcesWithFallback(
        config: SeanimeConfig,
        anilistId: Int,
        episodeNumber: Int,
        preferredProvider: String,
        allProviders: [SeanimeProvider],
        dub: Bool
    ) async throws -> SeanimeResolvedPlayback {
        let candidates = orderedProviders(from: allProviders, preferredId: preferredProvider, dub: dub)
        let fallbackList: [SeanimeProvider]
        if candidates.isEmpty {
            if dub {
                throw SeanimeError.noDubProviders
            }
            fallbackList = preferredProvider.isEmpty ? [] : [
                SeanimeProvider(id: preferredProvider, name: preferredProvider, lang: nil, episodeServers: nil, supportsDub: dub)
            ]
        } else {
            fallbackList = Array(candidates.prefix(6))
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
            ), !srcs.videoSources.isEmpty {
                return SeanimeResolvedPlayback(
                    providerId: prov.id,
                    providerName: prov.name,
                    episodes: eps,
                    sources: srcs,
                    checkedProviders: checkedNames
                )
            }
        }

        let audioLabel = dub ? "English Dub" : "Sub"
        let checkedText = checkedNames.isEmpty ? "none" : checkedNames.joined(separator: ", ")
        throw SeanimeError.noStreamFound("No \(audioLabel) streams available for Ep. \(episodeNumber) (checked: \(checkedText)).")
    }

    func preferredVideoSource(from sources: [SeanimeVideoSource], dub: Bool) -> SeanimeVideoSource? {
        if dub {
            if let dubMatch = sources.first(where: {
                let s = ($0.server ?? "").lowercased()
                let q = ($0.quality ?? "").lowercased()
                return s.contains("dub") || q.contains("dub")
            }) {
                return dubMatch
            }
        }
        return sources.first(where: { ($0.type ?? "").lowercased() == "m3u8" }) ?? sources.first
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
