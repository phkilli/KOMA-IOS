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

    var activeBaseURL: String? {
        let manual = manualBridgeURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !manual.isEmpty { return manual }
        return resolvedBridgeBaseURL
    }

    var isConfiguredOrDiscovered: Bool {
        activeBaseURL != nil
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
        guard let base = activeBaseURL, let url = URL(string: "\(base)/api/v1/health") else {
            return (false, 0, nil, "No PC Bridge URL discovered or configured")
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
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/search")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "page", value: String(page))
        ]
        return try await performJSON(url: comps.url!)
    }

    func fetchDetails(sourceId: String, url mediaURL: String) async throws -> PCBridgeMediaDetail {
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/details")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "url", value: mediaURL)
        ]
        return try await performJSON(url: comps.url!)
    }

    func fetchEpisodes(sourceId: String, url mediaURL: String) async throws -> [PCBridgeEpisode] {
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/episodes")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "url", value: mediaURL)
        ]
        return try await performJSON(url: comps.url!)
    }

    func fetchVideos(sourceId: String, url episodeURL: String) async throws -> [PCBridgeVideo] {
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/videos")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "url", value: episodeURL)
        ]
        return try await performJSON(url: comps.url!)
    }

    func fetchChapters(sourceId: String, url mediaURL: String) async throws -> [PCBridgeChapter] {
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/chapters")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "url", value: mediaURL)
        ]
        return try await performJSON(url: comps.url!)
    }

    func fetchPages(sourceId: String, url chapterURL: String) async throws -> [PCBridgePage] {
        let base = try requireBaseURL()
        var comps = URLComponents(string: "\(base)/api/v1/pages")!
        comps.queryItems = [
            URLQueryItem(name: "sourceId", value: sourceId),
            URLQueryItem(name: "url", value: chapterURL)
        ]
        return try await performJSON(url: comps.url!)
    }

    private func requireBaseURL() throws -> String {
        guard let base = activeBaseURL else {
            throw URLError(.cannotFindHost)
        }
        return base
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
        let base = try requireBaseURL()
        guard let url = URL(string: "\(base)\(path)") else { throw URLError(.badURL) }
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
