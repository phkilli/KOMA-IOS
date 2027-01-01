import Foundation
import Network
import Observation

// MARK: - Koma PC Aniyomi Bridge Models

struct PCBridgeSource: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let lang: String
    let kind: String // "anime" | "manga"
    let isNsfw: Bool?
}

struct PCBridgeMediaItem: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(sourceId)::\(url)" }
    let sourceId: String
    let url: String
    let title: String
    let thumbnailUrl: String?
}

struct PCBridgeMediaDetail: Codable, Sendable {
    let title: String
    let description: String?
    let thumbnailUrl: String?
    let genres: [String]?
    let status: String?
}

struct PCBridgeEpisode: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let name: String
    let episodeNumber: Double
}

struct PCBridgeVideo: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let quality: String
    let isM3u8: Bool?
}

struct PCBridgeChapter: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    let name: String
    let chapterNumber: Double
}

struct PCBridgePage: Codable, Identifiable, Hashable, Sendable {
    var id: String { "\(index)-\(imageUrl)" }
    let index: Int
    let imageUrl: String
}

struct PCBridgeHealthInfo: Hashable, Sendable {
    let ok: Bool
    let version: String
    let host: String
    let port: Int
    let capabilities: [String]
    let pinRequired: Bool
    let localItems: Int
}

struct PCBridgeLocalItem: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let mediaKey: String
    let title: String
    let mediaType: String // "anime" | "manga"
    let season: Int
    let number: Double
    let label: String
    let anilistId: Int?
    let coverUrl: String?
    let pageCount: Int
    let subtitleCount: Int
    let fileSizeBytes: Int64
}

struct DiscoveredPCBridgePeer: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let host: String
    let port: UInt16
    let capabilities: [String]
    let baseURL: String
}

// MARK: - Koma PC Aniyomi Bridge Client

@MainActor
@Observable
final class KomaPCBridgeService {
    static let shared = KomaPCBridgeService()
    nonisolated static let defaultBridgePort: Int = 45821

    var manualBridgeURL: String {
        didSet {
            UserDefaults.standard.set(manualBridgeURL, forKey: "koma_pc_bridge_manual_url")
            lastHealthError = nil
        }
    }

    var bridgePIN: String {
        didSet {
            if bridgePIN.isEmpty {
                KeychainHelper.delete(for: "koma_pc_bridge_pin")
            } else {
                KeychainHelper.save(bridgePIN, for: "koma_pc_bridge_pin")
            }
        }
    }

    /// Automatically route anime/manga requests through Koma Windows on home Wi-Fi
    /// whenever remote servers or direct iOS extensions fail or are unavailable.
    var autoUsePCOnHomeWiFi: Bool {
        didSet { UserDefaults.standard.set(autoUsePCOnHomeWiFi, forKey: "koma_pc_bridge_auto_home_wifi") }
    }

    private(set) var discoveredPeers: [DiscoveredPCBridgePeer] = []
    private(set) var discoveredBridgeName: String? = nil
    private(set) var discoveredBridgeHost: String? = nil
    private(set) var discoveredBridgePort: UInt16? = nil
    private(set) var discoveredBridgeCaps: [String] = []
    private(set) var resolvedBridgeBaseURL: String? = nil
    private(set) var cachedSources: [PCBridgeSource] = []
    private(set) var cachedLocalLibrary: [PCBridgeLocalItem] = []

    private(set) var isBridgeReachable: Bool = false
    private(set) var isProbingHealth: Bool = false
    private(set) var lastHealthInfo: PCBridgeHealthInfo? = nil
    private(set) var lastHealthLatencyMs: Int? = nil
    private(set) var lastHealthError: String? = nil

    @ObservationIgnored private let resolveQueue = DispatchQueue(label: "com.koma.pcbridge.resolve")
    @ObservationIgnored private var lastAutoProbeAt: Date = .distantPast
    @ObservationIgnored private var lastAutoProbedURL: String = ""

    private init() {
        self.manualBridgeURL = UserDefaults.standard.string(forKey: "koma_pc_bridge_manual_url") ?? ""
        self.bridgePIN = KeychainHelper.read(for: "koma_pc_bridge_pin") ?? ""
        if UserDefaults.standard.object(forKey: "koma_pc_bridge_auto_home_wifi") == nil {
            self.autoUsePCOnHomeWiFi = true
        } else {
            self.autoUsePCOnHomeWiFi = UserDefaults.standard.bool(forKey: "koma_pc_bridge_auto_home_wifi")
        }
    }

    /// Normalizes a user-entered or discovered PC Bridge address into a valid base URL string
    /// (trims whitespace, prepends `http://` if no scheme is present, appends the default port
    /// when none is specified for `http`, and strips trailing slashes).
    nonisolated static func normalizeBaseURL(_ raw: String, defaultPort: Int = defaultBridgePort) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()
        let withScheme: String
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            withScheme = trimmed
        } else {
            withScheme = "http://\(trimmed)"
        }

        guard var comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host,
              !host.isEmpty else {
            return nil
        }

        comps.scheme = scheme
        if comps.port == nil && scheme == "http" {
            comps.port = defaultPort
        }

        let cleanedPath = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        comps.path = cleanedPath.isEmpty ? "" : "/\(cleanedPath)"
        comps.query = nil
        comps.fragment = nil

        guard let normalized = comps.url?.absoluteString else { return nil }
        return normalized.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    var activeBaseURL: String? {
        if let manual = Self.normalizeBaseURL(manualBridgeURL) {
            return manual
        }
        if let resolved = resolvedBridgeBaseURL {
            return Self.normalizeBaseURL(resolved)
        }
        return nil
    }

    var isConfiguredOrDiscovered: Bool {
        activeBaseURL != nil
    }

    var canAutoFallbackToPC: Bool {
        autoUsePCOnHomeWiFi && isConfiguredOrDiscovered
    }

    var activeDisplayLabel: String {
        if let name = discoveredBridgeName, !name.isEmpty,
           manualBridgeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return activeBaseURL ?? "Windows PC"
    }

    func endpointURL(path: String, queryItems: [URLQueryItem]? = nil) -> URL? {
        guard let base = activeBaseURL else { return nil }
        let cleanPath = path.hasPrefix("/") ? path : "/\(path)"
        guard var comps = URLComponents(string: "\(base)\(cleanPath)") else { return nil }
        if let queryItems, !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        return comps.url
    }

    func handleDiscoveredBridgePeers(_ peers: [DiscoveredSyncPeer]) {
        let candidates = peers.filter { $0.bridgePort != nil || $0.platform == .windows }
        guard !candidates.isEmpty else {
            return
        }

        // Prefer peers advertising an explicit bridgePort TXT record
        let sorted = candidates.sorted { a, b in
            if (a.bridgePort != nil) != (b.bridgePort != nil) {
                return a.bridgePort != nil
            }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }

        var immediatePeers: [DiscoveredPCBridgePeer] = []
        for peer in sorted {
            let port = peer.bridgePort ?? UInt16(Self.defaultBridgePort)
            if let rawHost = peer.bridgeHost?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawHost.isEmpty,
               let base = Self.normalizeBaseURL("\(rawHost):\(port)", defaultPort: Int(port)) {
                immediatePeers.append(
                    DiscoveredPCBridgePeer(
                        id: peer.id,
                        name: peer.name,
                        host: rawHost,
                        port: port,
                        capabilities: peer.bridgeCaps,
                        baseURL: base
                    )
                )
            } else {
                resolveEndpointIPv4(peer: peer, port: port)
            }
        }

        if !immediatePeers.isEmpty {
            discoveredPeers = immediatePeers
            if let primary = immediatePeers.first {
                applyPrimaryDiscoveredPeer(primary)
                scheduleAutoProbeIfNeeded(for: primary.baseURL)
            }
        }
    }

    private func applyPrimaryDiscoveredPeer(_ peer: DiscoveredPCBridgePeer) {
        discoveredBridgeName = peer.name
        discoveredBridgeHost = peer.host
        discoveredBridgePort = peer.port
        discoveredBridgeCaps = peer.capabilities
        resolvedBridgeBaseURL = peer.baseURL
    }

    private func resolveEndpointIPv4(peer: DiscoveredSyncPeer, port: UInt16) {
        let conn = NWConnection(to: peer.endpoint, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let remote = conn.currentPath?.remoteEndpoint,
                   case .hostPort(let host, _) = remote {
                    let hostStr = Self.cleanHostString(host)
                    if !hostStr.isEmpty,
                       let base = Self.normalizeBaseURL("\(hostStr):\(port)", defaultPort: Int(port)) {
                        let resolvedPeer = DiscoveredPCBridgePeer(
                            id: peer.id,
                            name: peer.name,
                            host: hostStr,
                            port: port,
                            capabilities: peer.bridgeCaps,
                            baseURL: base
                        )
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            if let idx = self.discoveredPeers.firstIndex(where: { $0.id == resolvedPeer.id }) {
                                self.discoveredPeers[idx] = resolvedPeer
                            } else {
                                self.discoveredPeers.append(resolvedPeer)
                            }
                            if self.resolvedBridgeBaseURL == nil || self.discoveredBridgeName == resolvedPeer.name {
                                self.applyPrimaryDiscoveredPeer(resolvedPeer)
                                self.scheduleAutoProbeIfNeeded(for: resolvedPeer.baseURL)
                            }
                        }
                    }
                }
                conn.cancel()
            } else if case .failed = state {
                conn.cancel()
            }
        }
        conn.start(queue: resolveQueue)
    }

    private func scheduleAutoProbeIfNeeded(for baseURL: String) {
        let now = Date()
        if lastAutoProbedURL == baseURL && now.timeIntervalSince(lastAutoProbeAt) < 12 {
            return
        }
        lastAutoProbedURL = baseURL
        lastAutoProbeAt = now
        Task { @MainActor [weak self] in
            guard let self else { return }
            let health = await self.checkHealth()
            if health.ok {
                _ = try? await self.fetchSources()
            }
        }
    }

    @discardableResult
    func connectToDiscoveredPeer(_ peer: DiscoveredPCBridgePeer) async -> Bool {
        if !manualBridgeURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            manualBridgeURL = ""
        }
        applyPrimaryDiscoveredPeer(peer)
        let health = await checkHealth()
        if health.ok {
            _ = try? await fetchSources()
        }
        return health.ok
    }

    nonisolated private static func cleanHostString(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let addr):
            return "\(addr)".split(separator: "%").first.map(String.init) ?? ""
        case .ipv6(let addr):
            let s = "\(addr)".split(separator: "%").first.map(String.init) ?? ""
            return s.contains(":") ? "[\(s)]" : s
        case .name(let name, _):
            return name
        @unknown default:
            return ""
        }
    }

    func proxiedURL(pathOrURL: String) -> URL? {
        guard let base = activeBaseURL else { return URL(string: pathOrURL) }
        let full: String
        if pathOrURL.hasPrefix("http://") || pathOrURL.hasPrefix("https://") {
            full = pathOrURL
        } else if pathOrURL.hasPrefix("/") {
            full = "\(base)\(pathOrURL)"
        } else {
            full = "\(base)/\(pathOrURL)"
        }
        let pin = bridgePIN.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pin.isEmpty, var comps = URLComponents(string: full) else {
            return URL(string: full)
        }
        let existing = comps.percentEncodedQuery ?? ""
        if existing.contains("pin=") {
            return URL(string: full)
        }
        let encodedPin = pin.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pin
        comps.percentEncodedQuery = existing.isEmpty ? "pin=\(encodedPin)" : "\(existing)&pin=\(encodedPin)"
        return comps.url ?? URL(string: full)
    }

    func checkHealth() async -> (ok: Bool, latencyMs: Int, httpCode: Int?, detail: String) {
        guard let base = activeBaseURL, let url = endpointURL(path: "/api/v1/health") else {
            isBridgeReachable = false
            lastHealthError = "No PC address found or entered."
            return (false, 0, nil, "No PC address found or entered.")
        }
        isProbingHealth = true
        defer { isProbingHealth = false }

        let start = Date()
        var req = makeRequest(url: url)
        req.timeoutInterval = 4.5
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let healthy = (200...299).contains(code)
            lastHealthLatencyMs = ms

            if healthy {
                if let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] {
                    let caps = (dict["capabilities"] ?? "")
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                        .filter { !$0.isEmpty }
                    let info = PCBridgeHealthInfo(
                        ok: dict["ok"] != "false",
                        version: dict["version"] ?? "2.0.0",
                        host: dict["host"] ?? (URL(string: base)?.host ?? ""),
                        port: Int(dict["port"] ?? "") ?? Self.defaultBridgePort,
                        capabilities: caps,
                        pinRequired: dict["pinRequired"] == "true",
                        localItems: Int(dict["localItems"] ?? "") ?? 0
                    )
                    lastHealthInfo = info
                    if !info.capabilities.isEmpty {
                        discoveredBridgeCaps = info.capabilities
                    }
                }
                isBridgeReachable = true
                lastHealthError = nil
                return (true, ms, code, base)
            } else {
                isBridgeReachable = false
                let msg = code == 401 ? "PIN required — enter the PIN from Koma on your PC." : "HTTP \(code) from \(base)"
                lastHealthError = msg
                return (false, ms, code, msg)
            }
        } catch {
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            isBridgeReachable = false
            lastHealthLatencyMs = ms
            lastHealthError = error.localizedDescription
            return (false, ms, nil, error.localizedDescription)
        }
    }

    func fetchLocalLibrary() async throws -> [PCBridgeLocalItem] {
        let items: [PCBridgeLocalItem] = try await getJSON(path: "/api/v1/local/library")
        cachedLocalLibrary = items
        return items
    }

    func localSubtitleTracks(for itemId: String, count: Int) -> [SeanimeSubtitle] {
        guard count > 0 else { return [] }
        return (0..<count).compactMap { idx in
            guard let url = proxiedURL(pathOrURL: "/api/v1/local/subtitles/\(itemId)/\(idx)") else {
                return nil
            }
            return SeanimeSubtitle(
                url: url.absoluteString,
                language: count == 1 ? "PC Subtitle" : "PC Subtitle \(idx + 1)",
                isDefault: idx == 0
            )
        }
    }

    // MARK: - Automatic LAN Fallback Matchers (Local Folders -> SeanimeJS -> KomaJS -> PC Extensions)

    nonisolated static func isLikelyAdultSource(name: String, id: String, isNsfwFlag: Bool?) -> Bool {
        if isNsfwFlag == true { return true }
        let hay = (name + " " + id).lowercased()
        let substringTokens = [
            "hentai", "nhentai", "e-hentai", "exhentai", "pornhwa",
            "porn", "eroge", "hitomi", "luscious", "rule34", "nsfw",
            "18+", "doujin", "multporn", "tmohentai", "oppai", "fakku",
            "tsumino", "pururin"
        ]
        if substringTokens.contains(where: { hay.contains($0) }) {
            return true
        }
        let words = Set(hay.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        let exactWordTokens: Set<String> = ["hanime", "hanime1", "jav", "xxx"]
        return !words.isDisjoint(with: exactWordTokens)
    }

    private static func normalizeForMatch(_ raw: String) -> String {
        let lowered = raw.lowercased()
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let scalars = lowered.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    private func prioritizedSources(kind: String, includeNsfw: Bool) async -> [PCBridgeSource] {
        var sources = cachedSources
        if sources.isEmpty || !isBridgeReachable {
            let health = await checkHealth()
            guard health.ok else { return [] }
            if let fetched = try? await fetchSources() {
                sources = fetched
            }
        }
        return sources
            .filter {
                $0.kind.lowercased() == kind.lowercased()
                    && (includeNsfw || !Self.isLikelyAdultSource(name: $0.name, id: $0.id, isNsfwFlag: $0.isNsfw))
            }
            .sorted { a, b in
                func rank(_ id: String) -> Int {
                    if id.hasPrefix("local:") { return 0 }
                    if id.hasPrefix("seanimejs:") { return 1 }
                    if id.hasPrefix("komajs:") { return 2 }
                    return 3
                }
                let ra = rank(a.id)
                let rb = rank(b.id)
                if ra != rb { return ra < rb }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    func autoMatchAnimeOnPC(
        titles: [String],
        anilistId: Int?,
        includeNsfw: Bool
    ) async -> (source: PCBridgeSource, media: PCBridgeMediaItem, episodes: [PCBridgeEpisode], localItems: [PCBridgeLocalItem])? {
        guard canAutoFallbackToPC else { return nil }
        let cleanTitles = titles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanTitles.isEmpty || anilistId != nil else { return nil }

        let sources = await prioritizedSources(kind: "anime", includeNsfw: includeNsfw)
        guard !sources.isEmpty else { return nil }

        var localItems: [PCBridgeLocalItem] = cachedLocalLibrary
        if sources.contains(where: { $0.id == "local:anime" }) {
            if let fetchedLocal = try? await fetchLocalLibrary() {
                localItems = fetchedLocal
            }
        }

        let normTargets = Set(cleanTitles.map { Self.normalizeForMatch($0) }.filter { $0.count >= 2 })

        for src in sources {
            if src.id == "local:anime" {
                let matchingLocal = localItems.filter { item in
                    guard item.mediaType == "anime" else { return false }
                    if let alId = anilistId, item.anilistId == alId { return true }
                    let norm = Self.normalizeForMatch(item.title)
                    return normTargets.contains(where: { !$0.isEmpty && (norm == $0 || norm.contains($0) || $0.contains(norm)) })
                }
                if let firstLocal = matchingLocal.first,
                   let eps = try? await fetchEpisodes(sourceId: src.id, url: firstLocal.mediaKey),
                   !eps.isEmpty {
                    let media = PCBridgeMediaItem(
                        sourceId: src.id,
                        url: firstLocal.mediaKey,
                        title: firstLocal.title,
                        thumbnailUrl: firstLocal.coverUrl
                    )
                    return (src, media, eps.sorted { $0.episodeNumber < $1.episodeNumber }, matchingLocal)
                }
                continue
            }

            guard let primaryQuery = cleanTitles.first else { continue }
            var hits = (try? await search(sourceId: src.id, query: primaryQuery)) ?? []
            if hits.isEmpty, cleanTitles.count > 1 {
                hits = (try? await search(sourceId: src.id, query: cleanTitles[1])) ?? []
            }
            guard !hits.isEmpty else { continue }

            let bestHit = hits.first(where: { hit in
                let norm = Self.normalizeForMatch(hit.title)
                return normTargets.contains(where: { norm == $0 })
            }) ?? hits.first(where: { hit in
                let norm = Self.normalizeForMatch(hit.title)
                return normTargets.contains(where: { !$0.isEmpty && (norm.contains($0) || $0.contains(norm)) })
            }) ?? hits[0]

            if let eps = try? await fetchEpisodes(sourceId: src.id, url: bestHit.url), !eps.isEmpty {
                return (src, bestHit, eps.sorted { $0.episodeNumber < $1.episodeNumber }, [])
            }
        }

        return nil
    }

    func autoMatchMangaOnPC(
        titles: [String],
        anilistId: Int?,
        includeNsfw: Bool
    ) async -> (source: PCBridgeSource, media: PCBridgeMediaItem, chapters: [PCBridgeChapter])? {
        guard canAutoFallbackToPC else { return nil }
        let cleanTitles = titles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleanTitles.isEmpty || anilistId != nil else { return nil }

        let sources = await prioritizedSources(kind: "manga", includeNsfw: includeNsfw)
        guard !sources.isEmpty else { return nil }

        let normTargets = Set(cleanTitles.map { Self.normalizeForMatch($0) }.filter { $0.count >= 2 })

        for src in sources {
            if src.id == "local:manga" {
                let localItems: [PCBridgeLocalItem]
                if let fetchedLocal = try? await fetchLocalLibrary() {
                    localItems = fetchedLocal
                } else {
                    localItems = cachedLocalLibrary
                }
                let matchingLocal = localItems.filter { item in
                    guard item.mediaType == "manga" else { return false }
                    if let alId = anilistId, item.anilistId == alId { return true }
                    let norm = Self.normalizeForMatch(item.title)
                    return normTargets.contains(where: { !$0.isEmpty && (norm == $0 || norm.contains($0) || $0.contains(norm)) })
                }
                if let firstLocal = matchingLocal.first,
                   let chs = try? await fetchChapters(sourceId: src.id, url: firstLocal.mediaKey),
                   !chs.isEmpty {
                    let media = PCBridgeMediaItem(
                        sourceId: src.id,
                        url: firstLocal.mediaKey,
                        title: firstLocal.title,
                        thumbnailUrl: firstLocal.coverUrl
                    )
                    return (src, media, chs.sorted { $0.chapterNumber < $1.chapterNumber })
                }
                continue
            }

            guard let primaryQuery = cleanTitles.first else { continue }
            var hits = (try? await search(sourceId: src.id, query: primaryQuery)) ?? []
            if hits.isEmpty, cleanTitles.count > 1 {
                hits = (try? await search(sourceId: src.id, query: cleanTitles[1])) ?? []
            }
            guard !hits.isEmpty else { continue }

            let bestHit = hits.first(where: { hit in
                let norm = Self.normalizeForMatch(hit.title)
                return normTargets.contains(where: { norm == $0 })
            }) ?? hits.first(where: { hit in
                let norm = Self.normalizeForMatch(hit.title)
                return normTargets.contains(where: { !$0.isEmpty && (norm.contains($0) || $0.contains(norm)) })
            }) ?? hits[0]

            if let chs = try? await fetchChapters(sourceId: src.id, url: bestHit.url), !chs.isEmpty {
                return (src, bestHit, chs.sorted { $0.chapterNumber < $1.chapterNumber })
            }
        }

        return nil
    }

    func fetchSources() async throws -> [PCBridgeSource] {
        let sources: [PCBridgeSource] = try await getJSON(path: "/api/v1/sources")
        cachedSources = sources
        return sources
    }

    func search(sourceId: String, query: String, page: Int = 1) async throws -> [PCBridgeMediaItem] {
        let url = try requireEndpointURL(
            path: "/api/v1/search",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "page", value: String(page))
            ]
        )
        return try await performJSON(url: url)
    }

    func fetchDetails(sourceId: String, url mediaURL: String) async throws -> PCBridgeMediaDetail {
        let url = try requireEndpointURL(
            path: "/api/v1/details",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "url", value: mediaURL)
            ]
        )
        return try await performJSON(url: url)
    }

    func fetchEpisodes(sourceId: String, url mediaURL: String) async throws -> [PCBridgeEpisode] {
        let url = try requireEndpointURL(
            path: "/api/v1/episodes",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "url", value: mediaURL)
            ]
        )
        return try await performJSON(url: url)
    }

    func fetchVideos(sourceId: String, url episodeURL: String) async throws -> [PCBridgeVideo] {
        let url = try requireEndpointURL(
            path: "/api/v1/videos",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "url", value: episodeURL)
            ]
        )
        return try await performJSON(url: url)
    }

    func fetchChapters(sourceId: String, url mediaURL: String) async throws -> [PCBridgeChapter] {
        let url = try requireEndpointURL(
            path: "/api/v1/chapters",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "url", value: mediaURL)
            ]
        )
        return try await performJSON(url: url)
    }

    func fetchPages(sourceId: String, url chapterURL: String) async throws -> [PCBridgePage] {
        let url = try requireEndpointURL(
            path: "/api/v1/pages",
            queryItems: [
                URLQueryItem(name: "sourceId", value: sourceId),
                URLQueryItem(name: "url", value: chapterURL)
            ]
        )
        return try await performJSON(url: url)
    }

    private func requireEndpointURL(path: String, queryItems: [URLQueryItem]? = nil) throws -> URL {
        guard activeBaseURL != nil else {
            throw URLError(.cannotFindHost)
        }
        guard let url = endpointURL(path: path, queryItems: queryItems) else {
            throw URLError(.badURL)
        }
        return url
    }

    private func makeRequest(url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        let pin = bridgePIN.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pin.isEmpty {
            req.setValue(pin, forHTTPHeaderField: "X-Koma-Pin")
        }
        return req
    }

    private func getJSON<T: Decodable>(path: String) async throws -> T {
        let url = try requireEndpointURL(path: path)
        return try await performJSON(url: url)
    }

    private func performJSON<T: Decodable>(url: URL) async throws -> T {
        let (data, resp) = try await URLSession.shared.data(for: makeRequest(url: url))
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
