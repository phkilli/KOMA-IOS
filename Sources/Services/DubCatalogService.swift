import Foundation

enum DubAvailability: String, Codable, Hashable, Sendable {
    case dubbed
    case incompleteDub
    case subOnly
    case unknown

    var hasEnglishDub: Bool {
        self == .dubbed || self == .incompleteDub
    }
}

private struct MALDubInfoPayload: Decodable {
    let dubbed: [Int]?
    let incomplete: [Int]?
}

actor DubCatalogService {
    static let shared = DubCatalogService()

    private static let remoteURL = URL(string: "https://raw.githubusercontent.com/MAL-Dubs/MAL-Dubs/main/data/dubInfo.json")!
    private static let cacheTTL: TimeInterval = 86_400 // 24 hours

    private var dubbedIDs: Set<Int> = []
    private var incompleteIDs: Set<Int> = []
    private var hasLoadedMemory = false
    private var lastFetchAt: Date = .distantPast

    private var cacheFileURL: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("mal_dubs.json")
    }

    func ensureLoaded() async {
        if !hasLoadedMemory {
            loadFromDiskCacheIfAvailable()
        }

        let isFresh = hasLoadedMemory && Date().timeIntervalSince(lastFetchAt) < Self.cacheTTL
        guard !isFresh else { return }

        var req = URLRequest(url: Self.remoteURL)
        req.timeoutInterval = 12
        req.cachePolicy = .reloadIgnoringLocalCacheData

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(MALDubInfoPayload.self, from: data) else {
            return
        }

        dubbedIDs = Set(decoded.dubbed ?? [])
        incompleteIDs = Set(decoded.incomplete ?? [])
        hasLoadedMemory = true
        lastFetchAt = Date()
        try? data.write(to: cacheFileURL, options: .atomic)
    }

    func availability(for malId: Int?, hasEnglishVA: Bool = false) async -> DubAvailability {
        await ensureLoaded()
        if let malId {
            if dubbedIDs.contains(malId) { return .dubbed }
            if incompleteIDs.contains(malId) { return .incompleteDub }
        }
        if hasEnglishVA {
            return .dubbed
        }
        if malId != nil && hasLoadedMemory {
            return .subOnly
        }
        return .unknown
    }

    func snapshot() async -> (dubbed: Set<Int>, incomplete: Set<Int>) {
        await ensureLoaded()
        return (dubbedIDs, incompleteIDs)
    }

    private func loadFromDiskCacheIfAvailable() {
        let url = cacheFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MALDubInfoPayload.self, from: data) else {
            return
        }
        dubbedIDs = Set(decoded.dubbed ?? [])
        incompleteIDs = Set(decoded.incomplete ?? [])
        hasLoadedMemory = true
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let modDate = attrs[.modificationDate] as? Date {
            lastFetchAt = modDate
        }
    }
}
