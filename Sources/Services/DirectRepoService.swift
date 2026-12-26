import Foundation
import SwiftUI

struct DirectRepoRecord: Codable, Identifiable, Hashable, Sendable {
    var id: String { url }
    let url: String
    var name: String
    var description: String?
    var specVersion: Int?
    var lastUpdatedAt: Date
    var modules: [DirectSourceModule]
}

enum DirectRepoError: LocalizedError {
    case invalidURL
    case httpError(Int)
    case invalidFormat(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Enter a valid http:// or https:// repo or manifest URL."
        case .httpError(let code):
            return "Server returned HTTP \(code)."
        case .invalidFormat(let msg):
            return "Invalid repo format: \(msg)"
        }
    }
}

private struct DirectRepoState: Codable {
    var repos: [DirectRepoRecord]
    var enabledModuleIds: [String]
}

private struct DirectIndexDTO: Decodable {
    let name: String?
    let description: String?
    let specVersion: Int?
    let sources: [DirectSourceEntryDTO]?
}

private struct DirectSourceEntryDTO: Decodable {
    let id: String
    let name: String
    let mediaType: String
    let version: String?
    let lang: String?
    let isNsfw: Bool?
    let audioModes: [String]?
    let scriptPath: String?
    let scriptUrl: String?
    let baseUrl: String?
}

@MainActor
final class DirectRepoService: ObservableObject {
    static let defaultKomaRepoURL = "https://raw.githubusercontent.com/phkilli/koma-repo/main/index.json"

    @Published private(set) var repos: [DirectRepoRecord] = []
    @Published private(set) var enabledModuleIds: Set<String> = []
    @Published var isRefreshing = false
    @Published var lastError: String?

    private static let fileManager = FileManager.default

    nonisolated private static var rootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport.appendingPathComponent("KomaDirectRepos", isDirectory: true)
    }

    nonisolated private static var scriptsDirectory: URL {
        rootDirectory.appendingPathComponent("scripts", isDirectory: true)
    }

    nonisolated private static var stateFileURL: URL {
        rootDirectory.appendingPathComponent("repos_state.json")
    }

    init() {
        Self.ensureDirectoryExcludedFromBackup(Self.rootDirectory)
        Self.ensureDirectoryExcludedFromBackup(Self.scriptsDirectory)
        loadState()
    }

    // MARK: - Module Queries

    var allModules: [DirectSourceModule] {
        repos.flatMap { $0.modules }
    }

    var enabledMangaModules: [DirectSourceModule] {
        allModules.filter { $0.mediaType == .manga && enabledModuleIds.contains($0.id) }
    }

    var enabledAnimeModules: [DirectSourceModule] {
        allModules.filter { $0.mediaType == .anime && enabledModuleIds.contains($0.id) }
    }

    func isModuleEnabled(_ moduleId: String) -> Bool {
        enabledModuleIds.contains(moduleId)
    }

    func setModuleEnabled(_ moduleId: String, enabled: Bool) {
        if enabled {
            enabledModuleIds.insert(moduleId)
        } else {
            enabledModuleIds.remove(moduleId)
        }
        saveState()
    }

    func module(byId id: String) -> DirectSourceModule? {
        allModules.first { $0.id == id }
    }

    func savedRepoURLs() -> [String] {
        repos.map { $0.url }
    }

    // MARK: - Repo Management

    @discardableResult
    func addRepo(urlString: String) async throws -> DirectRepoRecord {
        let clean = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: clean),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            throw DirectRepoError.invalidURL
        }

        let isNewRepo = !repos.contains(where: { $0.url.caseInsensitiveCompare(clean) == .orderedSame })
        let record = try await fetchAndCacheRepo(from: clean)

        if let idx = repos.firstIndex(where: { $0.url.caseInsensitiveCompare(clean) == .orderedSame }) {
            repos[idx] = record
        } else {
            repos.append(record)
        }

        if isNewRepo {
            for mod in record.modules where !mod.isNsfw {
                enabledModuleIds.insert(mod.id)
            }
        }

        saveState()
        return record
    }

    func removeRepo(urlString: String) {
        let removed = repos.filter { $0.url.caseInsensitiveCompare(urlString) == .orderedSame }
        repos.removeAll { $0.url.caseInsensitiveCompare(urlString) == .orderedSame }

        let remainingIds = Set(allModules.map(\.id))
        enabledModuleIds = enabledModuleIds.intersection(remainingIds)

        for repo in removed {
            for mod in repo.modules {
                let scriptFile = Self.cachedScriptURL(for: mod)
                try? Self.fileManager.removeItem(at: scriptFile)
            }
        }
        if repos.isEmpty {
            lastError = nil
        }
        saveState()
    }

    func refreshAllReposAndScripts() async {
        guard !repos.isEmpty else { return }
        isRefreshing = true
        lastError = nil
        defer { isRefreshing = false }

        var updatedRepos: [DirectRepoRecord] = []
        var errors: [String] = []

        for existing in repos {
            do {
                let refreshed = try await fetchAndCacheRepo(from: existing.url)
                updatedRepos.append(refreshed)
            } catch {
                updatedRepos.append(existing)
                errors.append("\(existing.name): \(error.localizedDescription)")
            }
        }

        repos = updatedRepos
        saveState()
        if !errors.isEmpty {
            lastError = errors.joined(separator: "\n")
        }
    }

    func mergeFromCloudSync(repoURLs: [String]?, enabledIds: [String]?) async {
        if let enabledIds {
            for id in enabledIds {
                enabledModuleIds.insert(id)
            }
            saveState()
        }

        guard let repoURLs, !repoURLs.isEmpty else { return }
        let existingSet = Set(repos.map { $0.url.lowercased() })
        var addedAny = false
        for urlStr in repoURLs {
            let trimmed = urlStr.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !existingSet.contains(trimmed.lowercased()) else { continue }
            if let record = try? await fetchAndCacheRepo(from: trimmed) {
                repos.append(record)
                if enabledIds == nil {
                    for mod in record.modules where !mod.isNsfw {
                        enabledModuleIds.insert(mod.id)
                    }
                }
                addedAny = true
            }
        }
        if addedAny {
            saveState()
        }
    }

    // MARK: - Script Caching

    nonisolated static func cachedScriptURL(for module: DirectSourceModule) -> URL {
        scriptsDirectory.appendingPathComponent("\(module.sanitizedFileKey).js")
    }

    nonisolated static func loadOrDownloadScript(for module: DirectSourceModule) async throws -> String {
        let localURL = cachedScriptURL(for: module)
        if FileManager.default.fileExists(atPath: localURL.path),
           let cached = try? String(contentsOf: localURL, encoding: .utf8),
           !cached.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return cached
        }
        return try await downloadAndCacheScript(for: module)
    }

    @discardableResult
    nonisolated static func downloadAndCacheScript(for module: DirectSourceModule) async throws -> String {
        guard let url = URL(string: module.scriptURL) else {
            throw DirectRepoError.invalidURL
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw DirectRepoError.httpError(http.statusCode)
        }
        guard let script = String(data: data, encoding: .utf8),
              !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DirectRepoError.invalidFormat("Downloaded script for \(module.name) was empty.")
        }

        ensureDirectoryExcludedFromBackup(scriptsDirectory)
        let target = cachedScriptURL(for: module)
        try script.write(to: target, atomically: true, encoding: .utf8)
        return script
    }

    // MARK: - Fetching & Parsing Index / Manifest

    private func fetchAndCacheRepo(from repoURLString: String) async throws -> DirectRepoRecord {
        guard let repoURL = URL(string: repoURLString) else {
            throw DirectRepoError.invalidURL
        }
        var req = URLRequest(url: repoURL)
        req.timeoutInterval = 20
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw DirectRepoError.httpError(http.statusCode)
        }

        let decoder = JSONDecoder()
        let baseFolderURL = repoURL.deletingLastPathComponent()

        if let indexDTO = try? decoder.decode(DirectIndexDTO.self, from: data),
           let entries = indexDTO.sources {
            let modules = entries.compactMap { entry -> DirectSourceModule? in
                buildModule(from: entry, repoURLString: repoURLString, baseFolderURL: baseFolderURL)
            }
            for mod in modules {
                _ = try? await Self.downloadAndCacheScript(for: mod)
            }
            let fallbackName = repoURL.host ?? "Direct Repo"
            return DirectRepoRecord(
                url: repoURLString,
                name: (indexDTO.name?.isEmpty == false) ? indexDTO.name! : fallbackName,
                description: indexDTO.description,
                specVersion: indexDTO.specVersion,
                lastUpdatedAt: Date(),
                modules: modules
            )
        }

        if let singleEntry = try? decoder.decode(DirectSourceEntryDTO.self, from: data),
           let mod = buildModule(from: singleEntry, repoURLString: repoURLString, baseFolderURL: baseFolderURL) {
            _ = try? await Self.downloadAndCacheScript(for: mod)
            return DirectRepoRecord(
                url: repoURLString,
                name: mod.name,
                description: "Single-module manifest",
                specVersion: 1,
                lastUpdatedAt: Date(),
                modules: [mod]
            )
        }

        throw DirectRepoError.invalidFormat("Expected Koma index.json or module manifest.json.")
    }

    private func buildModule(
        from entry: DirectSourceEntryDTO,
        repoURLString: String,
        baseFolderURL: URL
    ) -> DirectSourceModule? {
        let type = DirectMediaType(rawValue: entry.mediaType.lowercased()) ?? .manga
        let rawScript = (entry.scriptPath?.isEmpty == false ? entry.scriptPath : entry.scriptUrl) ?? ""
        let trimmedScript = rawScript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedScript.isEmpty else { return nil }

        let resolvedScriptURL: String
        if trimmedScript.lowercased().hasPrefix("http://") || trimmedScript.lowercased().hasPrefix("https://") {
            resolvedScriptURL = trimmedScript
        } else {
            let cleanRel = trimmedScript.hasPrefix("/") ? String(trimmedScript.dropFirst()) : trimmedScript
            resolvedScriptURL = baseFolderURL.appendingPathComponent(cleanRel).absoluteString
        }

        return DirectSourceModule(
            id: entry.id,
            name: entry.name,
            mediaType: type,
            version: entry.version ?? "1.0.0",
            lang: entry.lang ?? "en",
            isNsfw: entry.isNsfw ?? false,
            audioModes: entry.audioModes ?? [],
            scriptPath: trimmedScript,
            baseUrl: entry.baseUrl,
            repoURL: repoURLString,
            scriptURL: resolvedScriptURL
        )
    }

    // MARK: - Persistence

    nonisolated private static func ensureDirectoryExcludedFromBackup(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateFileURL),
              let decoded = try? JSONDecoder().decode(DirectRepoState.self, from: data) else {
            return
        }
        repos = decoded.repos
        enabledModuleIds = Set(decoded.enabledModuleIds)
    }

    private func saveState() {
        Self.ensureDirectoryExcludedFromBackup(Self.rootDirectory)
        let state = DirectRepoState(
            repos: repos,
            enabledModuleIds: Array(enabledModuleIds).sorted()
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: Self.stateFileURL, options: .atomic)
    }
}
