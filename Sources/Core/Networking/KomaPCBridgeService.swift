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

// MARK: - Koma PC Aniyomi Bridge Client

@MainActor
@Observable
final class KomaPCBridgeService {
    static let shared = KomaPCBridgeService()
    static let defaultBridgePort: Int = 45821

    var manualBridgeURL: String {
        didSet { UserDefaults.standard.set(manualBridgeURL, forKey: "koma_pc_bridge_manual_url") }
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

    private(set) var discoveredBridgeName: String? = nil
    private(set) var resolvedBridgeBaseURL: String? = nil
    private(set) var cachedSources: [PCBridgeSource] = []

    @ObservationIgnored private let resolveQueue = DispatchQueue(label: "com.koma.pcbridge.resolve")

    private init() {
        self.manualBridgeURL = UserDefaults.standard.string(forKey: "koma_pc_bridge_manual_url") ?? ""
        self.bridgePIN = KeychainHelper.read(for: "koma_pc_bridge_pin") ?? ""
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
        guard let bridgePeer = peers.first(where: { $0.bridgePort != nil }),
              let port = bridgePeer.bridgePort else {
            return
        }
        discoveredBridgeName = bridgePeer.name
        resolveEndpointIPv4(bridgePeer.endpoint, port: port)
    }

    private func resolveEndpointIPv4(_ endpoint: NWEndpoint, port: UInt16) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let remote = conn.currentPath?.remoteEndpoint,
                   case .hostPort(let host, _) = remote {
                    let hostStr = Self.cleanHostString(host)
                    if !hostStr.isEmpty {
                        Task { @MainActor [weak self] in
                            self?.resolvedBridgeBaseURL = "http://\(hostStr):\(port)"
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
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "pin" }) {
            items.append(URLQueryItem(name: "pin", value: pin))
        }
        comps.queryItems = items
        return comps.url
    }

    func checkHealth() async -> (ok: Bool, latencyMs: Int, httpCode: Int?, detail: String) {
        guard let base = activeBaseURL, let url = endpointURL(path: "/api/v1/health") else {
            return (false, 0, nil, "Invalid or unconfigured PC Bridge URL")
        }
        let start = Date()
        var req = makeRequest(url: url)
        req.timeoutInterval = 4.5
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return ((200...299).contains(code), ms, code, base)
        } catch {
            let ms = Int((Date().timeIntervalSince(start) * 1000).rounded())
            return (false, ms, nil, error.localizedDescription)
        }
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
